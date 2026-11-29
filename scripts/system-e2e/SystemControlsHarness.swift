//
//  SystemControlsHarness.swift
//  Luno
//
//  Drives the real system controls on this Mac and puts everything back:
//  volume and mute through Core Audio, brightness through DisplayServices,
//  the Shortcuts tool (listing, signing the helper), command timeouts,
//  silent screenshots and every Settings pane id. `--all` also flips dark
//  mode and back (asks for Automation permission the first time).
//

import AppKit
import CoreWLAN
import Foundation

@main
struct SystemControlsHarness {
    nonisolated(unsafe) static var failures = 0

    static func check(_ condition: Bool, _ message: String) {
        print("\(condition ? "PASS" : "FAIL")  \(message)")
        if !condition { failures += 1 }
    }

    static func skip(_ message: String) { print("SKIP  \(message)") }

    static func milliseconds(_ duration: Duration) -> Int {
        Int(duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000)
    }

    static func main() async {
        _ = NSApplication.shared
        let flipAppearance = CommandLine.arguments.contains("--all")
        let controls = SystemControls()

        // Settings panes: every id in the catalogue is installed with this macOS.
        let installed = installedSettingsExtensions()
        let missing = SettingsPaneCatalog.panes.map(\.pane.extensionIdentifier).filter { !installed.contains($0) }
        check(missing.isEmpty, "settings: all \(SettingsPaneCatalog.panes.count) panes exist" + (missing.isEmpty ? "" : " (missing \(missing))"))

        // Volume and mute, then restore.
        if let device = SystemVolume.defaultOutputDevice(), let original = SystemVolume.volume(of: device) {
            let originalMute = SystemVolume.isMuted(device)
            let set = await controls.perform(.volume(.to(23)))
            let afterSet = SystemVolume.volume(of: device) ?? -1
            let lowered = await controls.perform(.volume(.by(-10)))
            let afterLower = SystemVolume.volume(of: device) ?? -1
            let muted = await controls.perform(.mute(true))
            let isMuted = SystemVolume.isMuted(device)
            let toggled = await controls.perform(.mute(nil))
            let isUnmuted = SystemVolume.isMuted(device) == false
            _ = SystemVolume.setVolume(of: device, to: original)
            if let originalMute { _ = SystemVolume.setMuted(device, originalMute) }
            check(set.succeeded && abs(afterSet - 0.23) < 0.02 && set.summary == "volume 23%",
                  "volume: set to 23% in \(milliseconds(set.elapsed)) ms (\(set.summary))")
            check(lowered.succeeded && abs(afterLower - 0.13) < 0.02, "volume: down 10 points → \(lowered.summary)")
            if originalMute != nil {
                check(muted.summary == "muted" && isMuted == true && toggled.summary == "unmuted" && isUnmuted, "mute: on, then toggled off")
            } else {
                skip("mute: \(SystemVolume.deviceName(device)) has no mute control")
            }
            check(abs((SystemVolume.volume(of: device) ?? -1) - original) < 0.02, "volume: restored to \(Int(original * 100))%")
        } else {
            skip("volume: the current output has no software volume")
        }

        // Brightness on displays DisplayServices can read, then restore.
        let readable = DisplayBrightness.displays().compactMap { display in DisplayBrightness.level(of: display.id).map { (display, $0) } }
        if let (display, original) = readable.first {
            let target = original > 0.5 ? Int(original * 100) - 20 : Int(original * 100) + 20
            let result = await controls.perform(.brightness(.to(target)))
            try? await Task.sleep(for: .milliseconds(150))
            let now = DisplayBrightness.level(of: display.id) ?? -1
            for (each, level) in readable { _ = DisplayBrightness.apply(.to(Int((level * 100).rounded()))); _ = each }
            try? await Task.sleep(for: .milliseconds(150))
            let restored = DisplayBrightness.level(of: display.id) ?? -1
            check(result.succeeded && abs(now - Double(target) / 100) < 0.03,
                  "brightness: \(display.name) set to \(target)% in \(milliseconds(result.elapsed)) ms (\(result.summary))")
            check(abs(restored - original) < 0.03, "brightness: restored to \(Int((original * 100).rounded()))%")
        } else {
            skip("brightness: no display DisplayServices can read (external monitors use DDC)")
        }
        print("INFO  DDC external display services: \(DDCDisplayControl.externalServices().count)")

        // Commands: output and timeouts.
        let echoed = await ProcessRunner.run("/bin/echo", ["hello"])
        let started = ContinuousClock.now
        let slept = await ProcessRunner.run("/bin/sleep", ["5"], timeout: .milliseconds(300))
        let waited = ContinuousClock.now - started
        check(echoed.status == 0 && echoed.text == "hello" && slept.timedOut && waited < .seconds(2),
              "processes: output read; a hung command is stopped after its timeout (\(milliseconds(waited)) ms)")

        // Shortcuts: listing works and the helper builds and signs (not added).
        let listed = await ProcessRunner.run(ShortcutsCLI.path, ["list"])
        check(listed.status == 0, "shortcuts: the command line tool lists \(listed.text.split(separator: "\n").count) shortcut(s)")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("luno-helper-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let unsigned = folder.appendingPathComponent("unsigned.shortcut"), signed = folder.appendingPathComponent("Luno Helper.shortcut")
        if let data = try? PropertyListSerialization.data(fromPropertyList: HelperShortcut.workflow(), format: .binary, options: 0) {
            try? data.write(to: unsigned)
        }
        let signing = await ProcessRunner.run(ShortcutsCLI.path, ["sign", "--mode", "people-who-know-me", "--input", unsigned.path, "--output", signed.path])
        let magic = (try? Data(contentsOf: signed))?.prefix(4)
        check(signing.status == 0 && magic == Data("AEA1".utf8), "shortcuts: the Luno Helper workflow signs (\((try? Data(contentsOf: signed))?.count ?? 0) bytes)")
        try? FileManager.default.removeItem(at: folder)
        if await !controls.helper.isInstalled() {
            let blocked = await controls.perform(.doNotDisturb(true))
            check(!blocked.succeeded && blocked.detail?.contains("set up the Luno helper") == true,
                  "do not disturb: without the helper, Luno explains how to add it")
        } else {
            skip("do not disturb: Luno Helper is installed; not toggling your Focus")
        }

        // Screenshot (into a temporary folder, like the real command but not on the Desktop).
        let shots = FileManager.default.temporaryDirectory.appendingPathComponent("luno-shot-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
        let files = SystemControls.screenshotFileNames(at: Date(), displays: NSScreen.screens.count).map { shots.appendingPathComponent($0).path }
        let capture = await ProcessRunner.run("/usr/sbin/screencapture", ["-x"] + files)
        if capture.status == 0, files.allSatisfy({ FileManager.default.fileExists(atPath: $0) }) {
            check(true, "screenshot: \(files.count) silent capture(s), one per display")
        } else {
            skip("screenshot: this terminal has no Screen Recording permission")
        }
        try? FileManager.default.removeItem(at: shots)

        // Wi‑Fi: read only (turning it off would cut this Mac's network).
        if let interface = CWWiFiClient.shared().interface() {
            print("INFO  Wi‑Fi interface \(interface.interfaceName ?? "?") power \(interface.powerOn() ? "on" : "off") (not toggled)")
        }

        if flipAppearance {
            let original = SystemControls.isDarkModeOn
            let flipped = await controls.perform(.darkMode(!original))
            try? await Task.sleep(for: .milliseconds(500))
            let nowDark = SystemControls.isDarkModeOn
            let back = await controls.perform(.darkMode(original))
            check(flipped.succeeded && nowDark != original && back.succeeded,
                  "dark mode: flipped and back (\(flipped.summary)\(flipped.detail.map { "; \($0)" } ?? ""))")
        } else {
            print("INFO  dark mode is \(SystemControls.isDarkModeOn ? "on" : "off") (run with --all to flip it and back)")
        }

        print(failures == 0 ? "PASS  system controls" : "FAIL  \(failures) check(s)")
        exit(failures == 0 ? 0 : 1)
    }

    static func installedSettingsExtensions() -> Set<String> {
        let folder = URL(fileURLWithPath: "/System/Library/ExtensionKit/Extensions")
        let bundles = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return Set(bundles.compactMap { Bundle(url: $0)?.bundleIdentifier })
    }
}
