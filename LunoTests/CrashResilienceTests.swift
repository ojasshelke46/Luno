//
//  CrashResilienceTests.swift
//  LunoTests
//
//  Prompt 12H FIX 5: the 1 Dec crash (reading the keyboard layout off the
//  main thread while pressing cmd+w), crash relaunch, the Codex supervisor
//  and the browser link surviving drops.
//

import AppKit
import Testing
@testable import Luno

/// Stands in for the ComputerController actor: a background executor.
private actor BackgroundKeyPresser {
    func parse(_ text: String) throws -> KeyCombo { try KeyCombo.parse(text) }
}

@MainActor
struct CrashResilienceTests {
    @Test func letterKeysParseOffTheMainThreadWithoutTextInputSources() async throws {
        // Before any refresh: the US fallback, never Text Input Sources (which would trap here in a debug build).
        KeyboardLayoutCache.reset()
        let cold = try await BackgroundKeyPresser().parse("cmd+w")
        #expect(cold.text == "cmd+w" && cold.keyCode == 13 && cold.flags.contains(.maskCommand))
        // After the main actor reads the layout, the actor uses that map.
        let layout = KeyboardLayoutCache.refresh()
        let warm = try await BackgroundKeyPresser().parse("cmd+w")
        #expect(warm.keyCode == (layout["w"] ?? 13))
        // Named keys never needed a layout.
        #expect(try await BackgroundKeyPresser().parse("enter").keyCode == 36)
    }

    @Test func aRunThatDiedIsReportedAndRelaunchedOnce() {
        let now = Date(timeIntervalSince1970: 10_000)
        let crashed = RunMarker(pid: 41, startedAt: now.addingTimeInterval(-600), underDebugger: false, afterCrash: false)
        #expect(CrashRecovery.decide(stale: [crashed], now: now, underDebugger: false) == .init(previousRunCrashed: true, armWatchdog: true))
        // Stopped from Xcode: not a crash, and no watchdog while debugging.
        let debugged = RunMarker(pid: 42, startedAt: now.addingTimeInterval(-60), underDebugger: true, afterCrash: false)
        #expect(CrashRecovery.decide(stale: [debugged], now: now, underDebugger: true) == .init(previousRunCrashed: false, armWatchdog: false))
        // A relaunch that crashed again within a minute: tell the user, but don't loop.
        let loop = RunMarker(pid: 43, startedAt: now.addingTimeInterval(-20), underDebugger: false, afterCrash: true)
        #expect(CrashRecovery.decide(stale: [loop], now: now, underDebugger: false) == .init(previousRunCrashed: true, armWatchdog: false))
        #expect(CrashRecovery.decide(stale: [], now: now, underDebugger: false) == .init(previousRunCrashed: false, armWatchdog: true))
    }

    @Test func markersComeAndGo() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("luno-crash-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let dead = RunMarker(pid: 999_999, startedAt: Date().addingTimeInterval(-300), underDebugger: false, afterCrash: false)
        try JSONEncoder().encode(dead).write(to: folder.appendingPathComponent("999999.json"))
        let controller = CrashRecoveryController(folder: folder)
        // underDebugger keeps the test from arming a real watchdog.
        let decision = controller.launch(appPath: "/nonexistent", underDebugger: true, isAlive: { $0 == getpid() })
        #expect(decision.previousRunCrashed && !decision.armWatchdog)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(files == ["\(getpid()).json"])
        controller.terminate()
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test func theWatchdogRelaunchesOnlyWhenTheMarkerIsLeft() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("luno-watchdog-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for leavesMarker in [true, false] {
            let marker = folder.appendingPathComponent("run-\(leavesMarker).json"), relaunched = folder.appendingPathComponent("relaunched-\(leavesMarker)")
            try Data("{}".utf8).write(to: marker)
            // A stand-in for Luno that dies after half a second.
            let luno = Process()
            luno.executableURL = URL(fileURLWithPath: "/bin/sleep")
            luno.arguments = ["0.5"]
            try luno.run()
            let watchdog = Process()
            watchdog.executableURL = URL(fileURLWithPath: "/bin/sh")
            watchdog.arguments = ["-c", CrashRecovery.watchdogScript(pid: luno.processIdentifier, markerPath: marker.path,
                                                                      relaunch: "/usr/bin/touch \(CrashRecovery.shellQuoted(relaunched.path))", pollSeconds: 0.1)]
            try watchdog.run()
            if !leavesMarker { try FileManager.default.removeItem(at: marker) }  // a clean quit
            luno.waitUntilExit()
            try await Task.sleep(for: .milliseconds(700))
            #expect(FileManager.default.fileExists(atPath: relaunched.path) == leavesMarker)
            if watchdog.isRunning { watchdog.terminate() }
        }
        #expect(CrashRecovery.shellQuoted("it's here") == "'it'\\''s here'")
    }

    @Test func codexRestartsBackOffAndGiveUp() {
        let policy = HelperRestartPolicy()
        let now = Date(timeIntervalSince1970: 50_000)
        #expect(policy.delay(afterDeaths: [now], now: now) == .seconds(1))
        #expect(policy.delay(afterDeaths: [now - 30, now], now: now) == .seconds(2))
        let five = (0..<5).map { now - Double($0) * 10 }
        #expect(policy.delay(afterDeaths: five, now: now) == .seconds(16))
        #expect(policy.delay(afterDeaths: five + [now - 1], now: now) == nil)
        // Old deaths don't count.
        #expect(policy.delay(afterDeaths: [now - 900, now - 800, now], now: now) == .seconds(1))
    }

    @Test func outdatedExtensionsAreNamed() {
        #expect(BrowserBridge.isVersion("1.0.0", olderThan: "1.2.0"))
        #expect(BrowserBridge.isVersion("1.1.9", olderThan: "1.2"))
        #expect(!BrowserBridge.isVersion("1.2.0", olderThan: "1.2"))
        #expect(!BrowserBridge.isVersion("1.10.0", olderThan: "1.9.3"))
        let agent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/158.0.0.0 Safari/537.36"
        #expect(BrowserBridge.browserName(fromUserAgent: agent) == "Chrome 158")
        #expect(BrowserBridge.browserName(fromUserAgent: agent + " Edg/158.0.1") == "Edge 158")
        // The bundled manifest's version, whatever it is now, reads as a dotted version.
        #expect(BrowserBridge.bundledExtensionVersion.split(separator: ".").count == 3)
    }

    @Test func browserCommandsWaitForAReconnectAndPingIsReal() async throws {
        let path = "/tmp/luno-reconnect-\(getpid()).sock"
        let bridge = BrowserBridge(socketPath: path)
        bridge.reconnectGrace = .seconds(3)
        bridge.start()
        defer { bridge.stop() }
        #expect(await bridge.ping() == false)
        // A command sent while Chrome is away waits for the extension to come back.
        let pending = Task { ((try await bridge.send("tabs.list", timeout: .seconds(3)))["tabs"] as? [Any])?.count }
        try await Task.sleep(for: .milliseconds(400))
        let client = try FakeExtension(path: path, version: "1.0.0")
        #expect(try await pending.value == 0)
        #expect(await bridge.ping())
        #expect(bridge.lastPingMilliseconds != nil && bridge.lastHeard != nil)
        // An old copy that doesn't know a command: "reload the extension", not "Unknown command".
        #expect(bridge.isExtensionOutdated)
        let explained = bridge.explain(BrowserError(code: "unknown_command", message: "Unknown command agent.open"))
        #expect((explained as? BrowserError)?.code == "outdated_extension")
        #expect(bridge.outdatedExtensionMessage.contains("chrome://extensions"))
        shutdown(client.descriptor, SHUT_RDWR)
        Darwin.close(client.descriptor)
    }
}

/// The extension end of the socket: says hello, answers ping and tabs.list.
private final class FakeExtension: @unchecked Sendable {
    let descriptor: Int32
    init(path: String, version: String) throws {
        let opened = socket(AF_UNIX, SOCK_STREAM, 0)
        descriptor = opened
        guard var address = BrowserNativeHost.unixAddress(path) else { throw BrowserError(code: "x", message: "address") }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(opened, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard result == 0 else { throw BrowserError(code: "x", message: "connect") }
        let hello: [String: Any] = ["type": "hello", "version": version, "browser": "Mozilla/5.0 Chrome/158.0.0.0"]
        _ = BrowserNativeHost.writeFrame(descriptor, try JSONSerialization.data(withJSONObject: hello))
        let descriptor = self.descriptor
        Thread {
            while let frame = BrowserNativeHost.readFrame(descriptor),
                  let message = try? JSONSerialization.jsonObject(with: frame) as? [String: Any], let id = message["id"] as? Int {
                let result: [String: Any] = message["command"] as? String == "ping" ? ["pong": true] : ["tabs": []]
                let reply: [String: Any] = ["type": "response", "id": id, "ok": true, "result": result]
                if let data = try? JSONSerialization.data(withJSONObject: reply) { _ = BrowserNativeHost.writeFrame(descriptor, data) }
            }
        }.start()
    }
}
