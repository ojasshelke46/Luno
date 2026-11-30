//
//  ComputerPermissions.swift
//  Luno
//
//  The two extra permissions doing things on the Mac uses, both optional:
//   - Input Monitoring: the kill switch listens for your Escape, typing and
//     mouse while Luno drives.
//   - Automation (Apple Events): dark mode through System Events, and Music
//     and Spotify controls. macOS asks once per app.
//

import AppKit
import CoreGraphics

@MainActor
enum ComputerPermissions {
    static var hasInputMonitoring: Bool { CGPreflightListenEventAccess() }

    static func requestInputMonitoring() {
        if !CGRequestListenEventAccess(), let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    nonisolated static let systemEvents = "com.apple.systemevents"

    /// Whether Luno may send Apple Events to System Events; never prompts.
    nonisolated static func automationStatus(for bundleID: String = systemEvents, ask: Bool = false) -> OSStatus {
        var target = AEAddressDesc()
        let status = bundleID.withCString { pointer in
            AECreateDesc(typeApplicationBundleID, pointer, strlen(pointer), &target)
        }
        guard status == noErr else { return OSStatus(status) }
        defer { AEDisposeDesc(&target) }
        return AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, ask)
    }

    static var hasAutomation: Bool { automationStatus() == noErr }

    /// Asks macOS once (System Events must be running for the prompt).
    static func requestAutomation() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: systemEvents) {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in
                // The prompt blocks its thread until answered, so never on the main one.
                DispatchQueue.global().async {
                    let status = automationStatus(ask: true)
                    if status == OSStatus(errAEEventNotPermitted), let settings = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Automation") {
                        DispatchQueue.main.async { NSWorkspace.shared.open(settings) }
                    }
                }
            }
        }
    }
}
