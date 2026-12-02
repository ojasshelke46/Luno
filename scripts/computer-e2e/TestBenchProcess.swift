//
//  TestBenchProcess.swift
//  The bench (LunoTestBench) as a child process, shared by the agent-loop and
//  message-safety harnesses: its latest state, and stdin for "user" input.
//

import AppKit

struct BenchFailure: Error, CustomStringConvertible { let description: String; init(_ text: String) { description = text } }

/// The bench as a child process: its latest state, and stdin for "user" input.
@MainActor
final class TestBenchProcess {
    private let process = Process()
    private let output = Pipe()
    private let input = Pipe()
    private var buffer = Data()
    private(set) var state: [String: Any] = [:]

    func launch() throws {
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        process.arguments = ["--bench"]
        process.standardOutput = output
        process.standardInput = input
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            Task { @MainActor in self?.receive(data) }
        }
        try process.run()
    }

    func send(_ command: String) { input.fileHandleForWriting.write(Data((command + "\n").utf8)) }

    private func receive(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { state = object }
        }
    }

    func waitUntilActive() async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while state["active"] as? Bool != true {
            guard ContinuousClock.now < deadline else { throw BenchFailure("the bench isn't in front (someone else is using the Mac?)") }
            NSRunningApplication(processIdentifier: process.processIdentifier)?.activate()
            try await Task.sleep(for: .milliseconds(150))
        }
    }

    func expect(_ what: String, _ condition: ([String: Any]) -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(state) {
            guard ContinuousClock.now < deadline else { throw BenchFailure("\(what) (bench state: \(state))") }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    func stop() { if process.isRunning { process.terminate() } }
}

extension Dictionary where Key == String, Value == Any {
    func int(_ key: String) -> Int? { self[key] as? Int }
    func string(_ key: String) -> String? { self[key] as? String }
}
