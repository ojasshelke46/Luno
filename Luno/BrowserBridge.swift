//
//  BrowserBridge.swift
//  Luno
//
//  The app end of browser control: a Unix socket the native host connects
//  to, and `send(_:_:)` for agents. Commands go out as
//  { "type": "command", "id": n, "command": "page.read", "params": {…} } and
//  the extension answers { "type": "response", "id": n, "ok": true, "result": {…} }
//  (docs/browser-protocol.md). One browser connection at a time; a new one
//  replaces the old.
//

import Combine
import Foundation
import os

/// A decoded frame from the extension, handed from the socket's reader thread to the main actor.
nonisolated struct BrowserFrame: @unchecked Sendable {
    let object: [String: Any]
}

struct BrowserError: LocalizedError, Equatable {
    let code: String
    let message: String
    var errorDescription: String? { message }
}

@MainActor
final class BrowserBridge: ObservableObject {
    /// The connected browser's user agent, from the extension's hello.
    @Published private(set) var connectedBrowser: String?
    @Published private(set) var extensionVersion: String?

    var isConnected: Bool { connectedBrowser != nil }
    /// False after two real pings went unanswered on a connection that went quiet (Chrome
    /// frozen, the port dead behind a live socket). Anything from the extension sets it back.
    @Published private(set) var isResponsive = true
    /// Connected and answering: what "Chrome is available" means to the rest of Luno.
    var isAlive: Bool { isConnected && isResponsive }
    /// A connection quiet this long gets a ping (the extension's heartbeat is every 20 s).
    var livenessSilence: TimeInterval = 30
    var livenessInterval: Duration = .seconds(15)
    private var livenessTask: Task<Void, Never>?
    private var missedPings = 0
    /// When the extension last answered a ping or sent its heartbeat.
    @Published private(set) var lastHeard: Date?
    @Published private(set) var lastPingMilliseconds: Int?
    /// When the current connection began.
    @Published private(set) var connectedSince: Date?
    /// Times the extension came back by itself after a drop (Chrome restarted, the Mac slept,
    /// the service worker was idle), with how long it was gone. Settings → Browser shows them.
    struct Reconnect: Equatable, Sendable { let at: Date; let secondsAway: Double }
    @Published private(set) var reconnects: [Reconnect] = []
    private var droppedAt: Date?
    /// The last 60 commands and how long each took (ms), for the performance budget (< 800 ms each).
    private(set) var recentCommandTimes: [(command: String, milliseconds: Int)] = []

    private func recordTiming(_ command: String, since started: ContinuousClock.Instant) {
        let elapsed = ContinuousClock.now - started
        recentCommandTimes.append((command, Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)))
        if recentCommandTimes.count > 60 { recentCommandTimes.removeFirst(recentCommandTimes.count - 60) }
    }

    /// "Chrome 158" rather than the whole user-agent string.
    var browserDisplayName: String? { connectedBrowser.map(Self.browserName(fromUserAgent:)) }

    /// The extension files this build of Luno writes for "Load unpacked".
    static let bundledExtensionVersion: String = {
        guard let manifest = BrowserExtensionFiles.all.first(where: { $0.name == "manifest.json" }),
              let data = manifest.contents.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "0" }
        return object["version"] as? String ?? "0"
    }()

    /// Chrome still runs an older copy: unpacked extensions don't reload by themselves.
    var isExtensionOutdated: Bool {
        guard let extensionVersion else { return false }
        return Self.isVersion(extensionVersion, olderThan: Self.bundledExtensionVersion)
    }

    /// Writes this build's extension files over the unpacked copy; set by the app (tests leave it nil).
    var rewriteExtensionFiles: (() -> Bool)?
    private var askedToReloadVersion: String?

    /// Prompt 12K: an older extension connected. Luno rewrites the unpacked folder Chrome loads from and
    /// asks the extension to reload itself (1.5.0 and later understand it; 1.4.0 needs one manual reload).
    private func updateExtension() {
        guard let rewriteExtensionFiles, askedToReloadVersion != extensionVersion, rewriteExtensionFiles() else { return }
        askedToReloadVersion = extensionVersion
        LunoLog.note(LunoLog.browser, "browser", "extension \(extensionVersion ?? "?") is older than \(Self.bundledExtensionVersion): rewrote its files, asking it to reload")
        Task { [weak self] in _ = try? await self?.send("extension.reload", timeout: .seconds(3), waitsForReconnect: false) }
    }

    var outdatedExtensionMessage: String {
        "Chrome is running Luno extension \(extensionVersion ?? "?"), and this Luno needs \(Self.bundledExtensionVersion). Luno updated the files; versions from 1.5.0 reload by themselves. For this one, open chrome://extensions and click the reload arrow on Luno once."
    }

    private let server: BrowserSocketServer
    private var nextID = 0
    private var pending: [Int: CheckedContinuation<Reply, Error>] = [:]

    /// A decoded JSON result; only ever touched on the main actor.
    private struct Reply: @unchecked Sendable {
        let object: [String: Any]
    }
    private static let logger = Logger(subsystem: "in.luno.app", category: "browser")

    init(socketPath: String = BrowserNativeHost.socketPath) {
        server = BrowserSocketServer(path: socketPath)
    }

    func start() {
        server.start(
            // Decoded on the socket's reader thread: page text and screenshots never stall the UI.
            onFrame: { [weak self] data in
                guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
                let frame = BrowserFrame(object: object)
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.receive(frame.object) } }
            },
            onDisconnect: { [weak self] in MainActor.assumeIsolated { self?.disconnected() } }
        )
        livenessTask?.cancel()
        livenessTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let interval = self?.livenessInterval else { return }
                try? await Task.sleep(for: interval)
                await self?.checkLiveness()
            }
        }
    }

    /// 12G part 6: "connected" must mean a live port, so a quiet connection gets a real 2 s ping.
    private func checkLiveness() async {
        guard isConnected, let lastHeard, Date().timeIntervalSince(lastHeard) > livenessSilence else { return }
        if await ping() { return }
        missedPings += 1
        if missedPings >= 2, isResponsive {
            isResponsive = false
            LunoLog.note(LunoLog.browser, "browser", "Chrome's port is open but the extension isn't answering (2 pings missed)")
        }
    }

    private func heardFromExtension() {
        lastHeard = Date()
        missedPings = 0
        if !isResponsive {
            isResponsive = true
            LunoLog.note(LunoLog.browser, "browser", "the extension is answering again")
        }
    }

    func stop() {
        livenessTask?.cancel()
        server.stop()
        disconnected()
    }

    /// How long a command waits for the extension to reconnect (its service
    /// worker restarting, Luno relaunching) before it fails.
    var reconnectGrace: Duration = .seconds(3)

    /// A real round trip: the extension answers within 2 s or it's not there.
    @discardableResult
    func ping(timeout: Duration = .seconds(2)) async -> Bool {
        let started = ContinuousClock.now
        guard isConnected, (try? await send("ping", timeout: timeout, waitsForReconnect: false)) != nil else { return false }
        let elapsed = ContinuousClock.now - started
        lastPingMilliseconds = Int(elapsed.components.seconds * 1000) + Int(elapsed.components.attoseconds / 1_000_000_000_000_000)
        heardFromExtension()
        return true
    }

    /// Sends one command to the extension and waits for its result.
    func send(_ command: String, _ params: [String: Any] = [:], timeout: Duration = .seconds(30), waitsForReconnect: Bool = true) async throws -> [String: Any] {
        if !isConnected && waitsForReconnect {
            // Queue behind a reconnect instead of failing on a momentary drop.
            let deadline = ContinuousClock.now + reconnectGrace
            while !isConnected, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        guard isConnected else {
            throw BrowserError(code: "not_connected", message: "Chrome isn't connected to Luno. Set up the Luno extension in Luno's Settings.")
        }
        nextID += 1
        let id = nextID
        let started = ContinuousClock.now
        defer { if command != "ping" { recordTiming(command, since: started) } }
        let message: [String: Any] = ["type": "command", "id": id, "command": command, "params": params]
        let frame = try JSONSerialization.data(withJSONObject: message)
        let reply: Reply = try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            server.send(frame)
            Task { [weak self] in
                try? await Task.sleep(for: timeout)
                self?.resolve(id, .failure(BrowserError(code: "timeout", message: "Chrome didn't answer \(command) in time.")))
            }
        }
        return reply.object
    }

    /// An unknown command from an older extension becomes "reload the extension".
    func explain(_ error: Error) -> Error {
        guard let browserError = error as? BrowserError, browserError.code == "unknown_command", isExtensionOutdated else { return error }
        return BrowserError(code: "outdated_extension", message: outdatedExtensionMessage)
    }

    nonisolated static func isVersion(_ version: String, olderThan other: String) -> Bool {
        let left = version.split(separator: ".").map { Int($0) ?? 0 }, right = other.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(left.count, right.count) {
            let a = index < left.count ? left[index] : 0, b = index < right.count ? right[index] : 0
            if a != b { return a < b }
        }
        return false
    }

    nonisolated static func browserName(fromUserAgent agent: String) -> String {
        for (token, name) in [("Edg/", "Edge"), ("Brave/", "Brave"), ("OPR/", "Opera"), ("Vivaldi/", "Vivaldi"), ("Arc/", "Arc"), ("Chrome/", "Chrome")] {
            if let range = agent.range(of: token) {
                let major = agent[range.upperBound...].prefix { $0.isNumber }
                return major.isEmpty ? name : "\(name) \(major)"
            }
        }
        return agent.contains("Mozilla/") ? "Chrome" : agent
    }

    private func receive(_ message: [String: Any]) {
        switch message["type"] as? String {
        case "hello":
            connectedBrowser = message["browser"] as? String ?? "Chrome"
            extensionVersion = message["version"] as? String
            heardFromExtension()
            connectedSince = Date()
            if let droppedAt {
                reconnects.append(Reconnect(at: Date(), secondsAway: Date().timeIntervalSince(droppedAt)))
                if reconnects.count > 20 { reconnects.removeFirst(reconnects.count - 20) }
                self.droppedAt = nil
            }
            Self.logger.info("🌐 browser connected · extension \(self.extensionVersion ?? "?", privacy: .public)")
            LunoLog.note(LunoLog.browser, "browser", "extension connected · \(connectedBrowser ?? "?") \(extensionVersion ?? "?")")
            if isExtensionOutdated { updateExtension() }
        case "heartbeat":
            heardFromExtension()
        case "response":
            guard let id = message["id"] as? Int else { return }
            heardFromExtension()
            if message["ok"] as? Bool == true {
                resolve(id, .success(Reply(object: message["result"] as? [String: Any] ?? [:])))
            } else {
                let error = message["error"] as? [String: Any]
                resolve(id, .failure(BrowserError(code: error?["code"] as? String ?? "failed", message: error?["message"] as? String ?? "The browser command failed.")))
            }
        default:
            break
        }
    }

    private func resolve(_ id: Int, _ result: Result<Reply, Error>) {
        pending.removeValue(forKey: id)?.resume(with: result)
    }

    private func disconnected() {
        if connectedBrowser != nil {
            Self.logger.info("🌐 browser disconnected")
            LunoLog.note(LunoLog.browser, "browser", "extension disconnected")
        }
        if connectedBrowser != nil { droppedAt = Date() }
        connectedBrowser = nil
        extensionVersion = nil
        connectedSince = nil
        missedPings = 0
        isResponsive = true
        for id in Array(pending.keys) {
            resolve(id, .failure(BrowserError(code: "disconnected", message: "Chrome disconnected from Luno.")))
        }
    }
}

/// POSIX Unix-socket server. Accepting and reading happen on background
/// threads; frames are delivered on the reader thread, disconnects on the main queue.
nonisolated final class BrowserSocketServer: @unchecked Sendable {
    private let path: String
    private let lock = NSLock()
    private var listener: Int32 = -1
    private var client: Int32 = -1
    private let writer = DispatchQueue(label: "in.luno.browser.write")

    init(path: String) {
        self.path = path
    }

    func start(onFrame: @escaping @Sendable (Data) -> Void, onDisconnect: @escaping @Sendable () -> Void) {
        lock.lock()
        guard listener < 0 else { lock.unlock(); return }
        lock.unlock()
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        unlink(path)
        guard var address = BrowserNativeHost.unixAddress(path) else { return }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, listen(descriptor, 4) == 0 else { close(descriptor); return }
        chmod(path, 0o600)
        lock.lock(); listener = descriptor; lock.unlock()

        Thread { [weak self] in
            while let self {
                let accepted = accept(descriptor, nil, nil)
                guard accepted >= 0 else {
                    if errno == EINTR { continue }
                    return  // listener closed
                }
                var noSigPipe: Int32 = 1
                setsockopt(accepted, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
                self.lock.lock()
                let previous = self.client
                self.client = accepted
                self.lock.unlock()
                if previous >= 0 { shutdown(previous, SHUT_RDWR) }
                Thread {
                    while let frame = BrowserNativeHost.readFrame(accepted) {
                        onFrame(frame)  // on this reader thread; the bridge hops to main after decoding
                    }
                    self.lock.lock()
                    let wasCurrent = self.client == accepted
                    if wasCurrent { self.client = -1 }
                    self.lock.unlock()
                    close(accepted)
                    if wasCurrent { DispatchQueue.main.async { onDisconnect() } }
                }.start()
            }
        }.start()
    }

    func send(_ frame: Data) {
        lock.lock()
        let descriptor = client
        lock.unlock()
        guard descriptor >= 0 else { return }
        writer.async { BrowserNativeHost.writeFrame(descriptor, frame) }
    }

    func stop() {
        lock.lock()
        let listening = listener, connected = client
        listener = -1
        client = -1
        lock.unlock()
        if connected >= 0 { shutdown(connected, SHUT_RDWR) }
        if listening >= 0 { shutdown(listening, SHUT_RDWR); close(listening) }
        unlink(path)
    }
}
