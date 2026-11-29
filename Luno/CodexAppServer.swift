// The app-server owns ChatGPT credentials and the localhost OAuth callback.
// Only newline-delimited JSON crosses these pipes. Large screenshot writes
// and blocking reads must never run on the hotkey/UI thread.
import Foundation

@MainActor
final class CodexAppServer {
    typealias Object = [String: Any]
    @MainActor private final class Reply {
        let object: Object
        init(_ object: Object) { self.object = object }
    }

    private struct Pending {
        let complete: (Result<Reply, Error>) -> Void
        let timeout: Task<Void, Never>
    }

    private var child: Process?
    private var input: FileHandle?
    private var pending: [Int: Pending] = [:]
    private var nextID = 0
    private var initialization: Task<Void, Error>?
    private let writer = DispatchQueue(label: "in.luno.codex.stdin")
    var onNotification: ((String, Object) -> Void)?
    var onDisconnect: (() -> Void)?
    let directory: URL

    init() {
        directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Luno/Voice", isDirectory: true)
    }

    private func executable() throws -> URL {
        let env = ProcessInfo.processInfo.environment
        let localCLI = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/codex").path
        let paths = [env["LUNO_CODEX_EXECUTABLE"], localCLI, "/opt/homebrew/bin/codex", "/usr/local/bin/codex",
                     "/Applications/Codex.app/Contents/Resources/codex",
                     "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex"].compactMap { $0 }
        let inheritedPaths = (env["PATH"] ?? "").split(separator: ":").filter { $0.hasPrefix("/") }.map { "\($0)/codex" }
        guard let path = (paths + inheritedPaths).first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw BrainFailure("Codex was not found. Install the Codex CLI or set LUNO_CODEX_EXECUTABLE.")
        }
        return URL(fileURLWithPath: path)
    }

    func connect() async throws {
        try Task.checkCancellation()
        if let initialization { return try await initialization.value }
        try launch()
        let task = Task {
            _ = try await request("initialize", ["clientInfo": ["name": "luno", "title": "Luno", "version": "1"],
                                                  "capabilities": ["experimentalApi": true]])
            try write(["method": "initialized"])
        }
        initialization = task
        let process = child
        do { try await task.value } catch {
            if child === process { close() }
            throw error
        }
    }

    private func launch() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = try executable()
        process.currentDirectoryURL = directory
        process.arguments = ["app-server", "--listen", "stdio://",
                             "-c", "web_search=\"disabled\"", "-c", "model_provider=\"openai\"",
                             "--disable", "shell_tool", "--disable", "unified_exec",
                             "--disable", "apps", "--disable", "plugins", "--disable", "hooks",
                             "--disable", "computer_use", "--disable", "multi_agent"]
        let stdout = Pipe()
        let stdin = Pipe()
        // A terminated helper must produce EPIPE rather than SIGPIPE in Luno.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        process.standardOutput = stdout
        process.standardInput = stdin
        process.standardError = FileHandle.nullDevice
        try process.run()
        child = process
        input = stdin.fileHandleForWriting
        let reader = stdout.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var buffer = Data()
            while true {
                let bytes = reader.availableData
                if bytes.isEmpty { break }
                buffer.append(bytes)
                while let newline = buffer.firstIndex(of: 10) {
                    let line = Data(buffer[..<newline])
                    buffer.removeSubrange(...newline)
                    DispatchQueue.main.async { [weak self] in
                        guard let self, child === process else { return }
                        receive(line)
                    }
                }
            }
            DispatchQueue.main.async { [weak self] in
                if let self, child === process { close() }
            }
        }
    }

    func request(_ method: String, _ params: Object) async throws -> Object {
        try Task.checkCancellation()
        nextID += 1
        let id = nextID
        let reply: Reply = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let timeout = Task {
                    try? await Task.sleep(for: .seconds(15))
                    if !Task.isCancelled { resolve(id, .failure(BrainFailure("Codex timed out on \(method)"))) }
                }
                pending[id] = Pending(complete: { continuation.resume(with: $0) }, timeout: timeout)
                do { try write(["id": id, "method": method, "params": params]) }
                catch { resolve(id, .failure(error)) }
            }
        } onCancel: {
            Task { @MainActor in self.resolve(id, .failure(CancellationError())) }
        }
        return reply.object
    }

    private func write(_ message: Object) throws {
        guard let input, let child else { throw BrainFailure("Codex disconnected") }
        var bytes = try JSONSerialization.data(withJSONObject: message)
        bytes.append(10)
        let frame = bytes
        writer.async { [weak self] in
            do { try input.write(contentsOf: frame) } catch {
                DispatchQueue.main.async { [weak self] in
                    if let self, self.child === child { self.close() }
                }
            }
        }
    }

    private func receive(_ frame: Data) {
        guard let message = try? JSONSerialization.jsonObject(with: frame) as? Object else { return }
        if let method = message["method"] as? String {
            if let id = message["id"] {
                // The voice lane has no interactive tools or approval UI.
                try? write(["id": id, "error": ["code": -32601, "message": "Unsupported in voice mode"]])
            } else {
                onNotification?(method, message["params"] as? Object ?? [:])
            }
        } else if let id = message["id"] as? Int {
            if let result = message["result"] as? Object { resolve(id, .success(Reply(result))) }
            else { resolve(id, .failure(BrainFailure((message["error"] as? Object)?["message"] as? String ?? "Codex request failed"))) }
        }
    }

    private func resolve(_ id: Int, _ result: Result<Reply, Error>) {
        guard let call = pending.removeValue(forKey: id) else { return }
        call.timeout.cancel()
        call.complete(result)
    }

    func close() {
        let process = child
        child = nil
        initialization?.cancel()
        initialization = nil
        try? input?.close()
        input = nil
        if let process, process.isRunning { process.terminate() }
        for id in Array(pending.keys) { resolve(id, .failure(BrainFailure("Codex disconnected"))) }
        onDisconnect?()
    }
}
