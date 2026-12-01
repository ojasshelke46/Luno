//
//  ResilienceSanitizerHarness.swift
//  Prompt 12H FIX 5: the crash path under Thread Sanitizer and Address
//  Sanitizer. Many background "key presses" parse letter keys while the main
//  actor refreshes the layout cache, and the browser link drops and
//  reconnects while commands are in flight.
//
//    scripts/test-sanitizers.sh
//

import AppKit

private actor KeyPresser {
    func press(_ combo: String) throws -> KeyCombo { try KeyCombo.parse(combo) }
}

@main
struct ResilienceSanitizerHarness {
    static var failures = 0
    static func check(_ condition: Bool, _ what: String) {
        print(condition ? "PASS  \(what)" : "FAIL  \(what)")
        if !condition { failures += 1 }
    }

    static func main() async {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        // 1. The 1 Dec crash: letter keys parsed on background executors while the cache refreshes on main.
        KeyboardLayoutCache.reset()
        let presses = await withTaskGroup(of: Bool.self) { group in
            for index in 0..<200 {
                group.addTask { (try? await KeyPresser().press(index.isMultiple(of: 2) ? "cmd+w" : "cmd+shift+t")) != nil }
            }
            for _ in 0..<20 { KeyboardLayoutCache.refresh(); await Task.yield() }
            var ok = 0
            for await pressed in group where pressed { ok += 1 }
            return ok
        }
        check(presses == 200, "200 letter-key presses off the main thread while the layout refreshes")

        // 2. The browser link drops and comes back while commands wait.
        let path = "/tmp/luno-san-\(getpid()).sock"
        let bridge = BrowserBridge(socketPath: path)
        bridge.start()
        var answered = 0
        for round in 0..<3 {
            let waiting = (0..<5).map { _ in Task { (try? await bridge.send("ping", timeout: .seconds(3))) != nil } }
            try? await Task.sleep(for: .milliseconds(150))
            let descriptor = connectFakeExtension(path: path)
            for task in waiting where await task.value { answered += 1 }
            if descriptor >= 0 { shutdown(descriptor, SHUT_RDWR); close(descriptor) }
            try? await Task.sleep(for: .milliseconds(150))
            check(!bridge.isConnected, "round \(round + 1): the drop is noticed")
        }
        check(answered == 15, "15 commands queued across 3 drops all answered after the reconnect")
        bridge.stop()

        print(failures == 0 ? "All sanitizer checks passed" : "\(failures) sanitizer checks failed")
        exit(failures == 0 ? 0 : 1)
    }

    /// A stand-in extension that says hello and answers every command.
    static func connectFakeExtension(path: String) -> Int32 {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard var address = BrowserNativeHost.unixAddress(path) else { return -1 }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0, let hello = try? JSONSerialization.data(withJSONObject: ["type": "hello", "version": "1.2.0", "browser": "Chrome/158"]) else { return -1 }
        _ = BrowserNativeHost.writeFrame(descriptor, hello)
        Thread {
            while let frame = BrowserNativeHost.readFrame(descriptor),
                  let message = try? JSONSerialization.jsonObject(with: frame) as? [String: Any], let id = message["id"] as? Int,
                  let reply = try? JSONSerialization.data(withJSONObject: ["type": "response", "id": id, "ok": true, "result": ["pong": true]]) {
                _ = BrowserNativeHost.writeFrame(descriptor, reply)
            }
        }.start()
        return descriptor
    }
}
