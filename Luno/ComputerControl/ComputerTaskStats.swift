//
//  ComputerTaskStats.swift
//  Luno
//
//  How computer-control tasks go on this Mac, for Settings and the OJT
//  report: outcome, steps, time, lane and route per task. Never the request
//  itself. Kept in Application Support/Luno/computer-tasks.json (the real
//  app only; harnesses keep it in memory). The last 500 tasks.
//

import Combine
import Foundation

nonisolated struct ComputerTaskRecord: Codable, Equatable, Sendable {
    let date: Date
    /// done, failed, declined, refused, timedOut, stepLimit, stopped.
    let outcome: String
    let steps: Int
    let failedSteps: Int
    let seconds: Double
    let lane: String
    /// "whatsapp" or "planner".
    let route: String
}

nonisolated struct ComputerTaskSummary: Equatable, Sendable {
    let tasks: Int
    let finished: Int
    /// Finished out of those that ran to an end on their own (not stopped, declined or refused by you or a rule).
    let successRate: Double?
    let averageSteps: Double?
    let averageSeconds: Double?

    init(_ records: [ComputerTaskRecord]) {
        tasks = records.count
        let done = records.filter { $0.outcome == "done" }
        finished = done.count
        let attempted = records.filter { ["done", "failed", "timedOut", "stepLimit"].contains($0.outcome) }
        successRate = attempted.isEmpty ? nil : Double(done.count) / Double(attempted.count)
        averageSteps = done.isEmpty ? nil : Double(done.map(\.steps).reduce(0, +)) / Double(done.count)
        averageSeconds = done.isEmpty ? nil : done.map(\.seconds).reduce(0, +) / Double(done.count)
    }
}

@MainActor
final class ComputerTaskStats: ObservableObject {
    @Published private(set) var records: [ComputerTaskRecord] = []
    private let file: URL?
    static let limit = 500

    static var defaultFile: URL? {
        guard Bundle.main.bundleIdentifier == "in.luno.app",
              let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return support.appendingPathComponent("Luno/computer-tasks.json")
    }

    init(file: URL? = ComputerTaskStats.defaultFile) {
        self.file = file
        if let file, let data = try? Data(contentsOf: file) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            records = (try? decoder.decode([ComputerTaskRecord].self, from: data)) ?? []
        }
    }

    var summary: ComputerTaskSummary { ComputerTaskSummary(records) }

    func record(_ report: ComputerTaskRunner.Report, route: String) {
        let outcome: String = switch report.outcome {
        case .done: "done"
        case .failed: "failed"
        case .declined: "declined"
        case .refused: "refused"
        case .timedOut: "timedOut"
        case .stepLimit: "stepLimit"
        case .stopped: "stopped"
        }
        let seconds = Double(report.elapsed.components.seconds) + Double(report.elapsed.components.attoseconds) / 1e18
        records.append(ComputerTaskRecord(date: Date(), outcome: outcome, steps: report.steps.count, failedSteps: report.steps.filter { !$0.succeeded }.count,
                                          seconds: (seconds * 10).rounded() / 10, lane: report.lane.rawValue, route: route))
        if records.count > Self.limit { records.removeFirst(records.count - Self.limit) }
        save()
    }

    private func save() {
        guard let file else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted]
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoder.encode(records).write(to: file, options: .atomic)
    }
}
