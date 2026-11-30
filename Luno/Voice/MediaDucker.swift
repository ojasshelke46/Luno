//
//  MediaDucker.swift
//  Luno
//
//  While the user holds the talk keys, whatever is playing gets quieter: the
//  system volume drops to 20% of where it was and comes back the moment
//  the keys are released (unless the user changed it meanwhile). Settings →
//  Microphone: "Lower other sounds while I talk" (on by default) and "Also
//  pause music and videos" (off by default), which pauses Spotify, Music
//  and playing media in Chrome (through the Luno extension) and resumes
//  only what Luno paused.
//

import AppKit
import AudioToolbox
import CoreAudio
import Foundation

@MainActor
final class MediaDucker {
    /// Volume of the default output device, 0…1 (nil when it has no adjustable volume).
    var readVolume: () -> Float? = MediaDucker.systemVolume
    var writeVolume: (Float) -> Void = MediaDucker.setSystemVolume
    /// Runs an AppleScript and returns its text result (off the main thread).
    var runScript: @Sendable (String) async -> String? = MediaDucker.appleScript
    var isRunning: (String) -> Bool = { bundleID in !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }
    /// The Luno extension: pauses audible tabs and resumes them.
    var browser: BrowserBridge?

    static let duckedShare: Float = 0.2
    static let players = [("com.spotify.client", "Spotify"), ("com.apple.Music", "Music")]

    /// Also pause Spotify, Music and Chrome media (not just lower the volume).
    var pausesPlayers = false
    private(set) var isDucked = false
    private var savedVolume: Float?
    private var duckedVolume: Float?
    private var pausedPlayers: [String] = []
    private var pausedTabs: [Int] = []
    private var pauseTask: Task<Void, Never>?

    func duck() {
        guard !isDucked else { return }
        isDucked = true
        if let volume = readVolume(), volume > 0.01 {
            savedVolume = volume
            duckedVolume = volume * Self.duckedShare
            writeVolume(volume * Self.duckedShare)
        }
        guard pausesPlayers else { return }
        // Pausing talks to other apps: off the key press's critical path.
        let script = runScript
        let candidates = Self.players.filter { isRunning($0.0) }.map(\.1)
        let browser = browser
        pauseTask = Task { [weak self] in
            var paused: [String] = []
            for name in candidates {
                // "is running" never launches the app; only a playing player is paused.
                let result = await script("""
                if application "\(name)" is running then
                    tell application "\(name)"
                        if player state is playing then
                            pause
                            return "paused"
                        end if
                    end tell
                end if
                return ""
                """)
                if result == "paused" { paused.append(name) }
            }
            var tabs: [Int] = []
            if let browser, browser.isConnected, let reply = try? await browser.send("media.pause", timeout: .seconds(2)) {
                tabs = (reply["pausedTabs"] as? [Any])?.compactMap { ($0 as? NSNumber)?.intValue } ?? []
            }
            self?.pausedPlayers = paused
            self?.pausedTabs = tabs
            if !paused.isEmpty || !tabs.isEmpty {
                LunoLog.note(LunoLog.controller, "mic", "paused \(paused.joined(separator: ", "))\(tabs.isEmpty ? "" : " and \(tabs.count) Chrome tab(s)") while listening")
            }
        }
    }

    func restore() {
        guard isDucked else { return }
        isDucked = false
        // Only if the user didn't change the volume meanwhile.
        if let savedVolume, let duckedVolume, let now = readVolume(), abs(now - duckedVolume) < 0.02 { writeVolume(savedVolume) }
        savedVolume = nil
        duckedVolume = nil
        let script = runScript
        let browser = browser
        let pending = pauseTask
        Task { [weak self] in
            await pending?.value
            guard let self, !self.isDucked else { return }
            let players = pausedPlayers, tabs = pausedTabs
            pausedPlayers = []
            pausedTabs = []
            for name in players { _ = await script("tell application \"\(name)\" to play") }
            if !tabs.isEmpty, let browser { _ = try? await browser.send("media.resume", ["tabIds": tabs], timeout: .seconds(2)) }
        }
    }

    // MARK: System

    nonisolated static func appleScript(_ source: String) async -> String? {
        await Task.detached(priority: .userInitiated) {
            var error: NSDictionary?
            return NSAppleScript(source: source)?.executeAndReturnError(&error).stringValue
        }.value
    }

    nonisolated private static func volumeAddress() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                   mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    }

    nonisolated private static func defaultOutputDevice() -> AudioDeviceID? {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr, device != 0 else { return nil }
        return device
    }

    nonisolated static func systemVolume() -> Float? {
        guard let device = defaultOutputDevice() else { return nil }
        var address = volumeAddress()
        var volume = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectHasProperty(device, &address), AudioObjectGetPropertyData(device, &address, 0, nil, &size, &volume) == noErr else { return nil }
        return volume
    }

    nonisolated static func setSystemVolume(_ volume: Float) {
        guard let device = defaultOutputDevice() else { return }
        var address = volumeAddress()
        var value = Float32(min(max(volume, 0), 1))
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)
    }
}
