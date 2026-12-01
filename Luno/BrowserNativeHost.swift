//
//  BrowserNativeHost.swift
//  Luno
//
//  Chrome's native messaging host for the Luno extension is the Luno binary
//  itself: Chrome launches it with the extension's origin as an argument
//  ("chrome-extension://<id>/"), `LunoMain` sees that and runs this relay
//  instead of the app. The relay joins two byte streams with the same
//  framing (a 4-byte little-endian length, then UTF-8 JSON):
//
//    Chrome  ⇄ stdin/stdout ⇄ this process ⇄ Unix socket ⇄ the running Luno app
//
//  If Luno isn't running, the relay keeps retrying the socket and re-sends
//  the extension's hello when it connects, so the order of launch doesn't
//  matter. It never looks inside messages beyond their type.
//

import Foundation

nonisolated enum BrowserNativeHost {
    static let hostName = "in.luno.browser"
    static let extensionID = "kmnjblgfmdnmgpephacmkaiefcidkimk"
    /// Chrome refuses host messages over 1 MB; Luno keeps frames well under.
    static let maximumFrameBytes = 1_048_576

    static func isHostLaunch(_ arguments: [String]) -> Bool {
        arguments.dropFirst().contains { $0.hasPrefix("chrome-extension://") }
    }

    /// The app listens here; only this user can reach it (0600, in ~/Library).
    static var socketPath: String {
        if let override = ProcessInfo.processInfo.environment["LUNO_BROWSER_SOCKET"], !override.isEmpty { return override }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Luno/browser.sock").path
    }

    // MARK: - Framing

    static func readFrame(_ descriptor: Int32) -> Data? {
        guard let header = readExactly(descriptor, count: 4) else { return nil }
        let length = header.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) }
        guard length <= UInt32(maximumFrameBytes * 4) else { return nil }
        return length == 0 ? Data() : readExactly(descriptor, count: Int(length))
    }

    @discardableResult
    static func writeFrame(_ descriptor: Int32, _ payload: Data) -> Bool {
        var length = UInt32(payload.count).littleEndian
        var frame = Data(bytes: &length, count: 4)
        frame.append(payload)
        return frame.withUnsafeBytes { buffer -> Bool in
            var offset = 0
            guard let base = buffer.baseAddress else { return buffer.isEmpty }
            while offset < buffer.count {
                let written = write(descriptor, base + offset, buffer.count - offset)
                if written < 0 && errno == EINTR { continue }
                guard written > 0 else { return false }
                offset += written
            }
            return true
        }
    }

    private static func readExactly(_ descriptor: Int32, count: Int) -> Data? {
        var data = Data(count: count)
        var offset = 0
        while offset < count {
            let received = data.withUnsafeMutableBytes { bytes -> Int in
                guard let base = bytes.baseAddress else { return -1 }
                return read(descriptor, base + offset, count - offset)
            }
            if received < 0 && errno == EINTR { continue }
            guard received > 0 else { return nil }
            offset += received
        }
        return data
    }

    // MARK: - Unix sockets

    static func unixAddress(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: bytes)
            buffer[bytes.count] = 0
        }
        return address
    }

    static func connectSocket(_ path: String) -> Int32? {
        guard var address = unixAddress(path) else { return nil }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        var noSigPipe: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard result == 0 else { close(descriptor); return nil }
        return descriptor
    }

    // MARK: - Relay

    private final class RelayState: @unchecked Sendable {
        private let lock = NSLock()
        private var socketDescriptor: Int32 = -1
        private var hello: Data?

        func setSocket(_ descriptor: Int32) -> Data? {
            lock.lock(); defer { lock.unlock() }
            socketDescriptor = descriptor
            return hello
        }

        func clearSocket(_ descriptor: Int32) {
            lock.lock(); defer { lock.unlock() }
            if socketDescriptor == descriptor { socketDescriptor = -1 }
        }

        /// Chrome → app. Remembers the hello so a later app connection gets it.
        func forwardFromBrowser(_ frame: Data) {
            lock.lock()
            if (try? JSONSerialization.jsonObject(with: frame) as? [String: Any])?["type"] as? String == "hello" { hello = frame }
            let descriptor = socketDescriptor
            lock.unlock()
            if descriptor >= 0 { BrowserNativeHost.writeFrame(descriptor, frame) }
        }
    }

    /// Runs the relay until Chrome closes the port, then exits.
    static func run() -> Never {
        signal(SIGPIPE, SIG_IGN)
        let state = RelayState()
        let path = socketPath
        let appToBrowser = Thread {
            while true {
                guard let descriptor = connectSocket(path) else {
                    Thread.sleep(forTimeInterval: 1)
                    continue
                }
                if let hello = state.setSocket(descriptor) { writeFrame(descriptor, hello) }
                while let frame = readFrame(descriptor) {
                    guard frame.count <= maximumFrameBytes else { continue }
                    writeFrame(STDOUT_FILENO, frame)
                }
                state.clearSocket(descriptor)
                close(descriptor)
                Thread.sleep(forTimeInterval: 0.5)
            }
        }
        appToBrowser.start()
        // Chrome closing stdin means the extension disconnected.
        while let frame = readFrame(STDIN_FILENO) {
            state.forwardFromBrowser(frame)
        }
        exit(0)
    }
}
