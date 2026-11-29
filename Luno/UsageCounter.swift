//
//  UsageCounter.swift
//  Luno
//
//  Today's questions and background jobs, counted on this Mac for the panel
//  and the hub. Resets at local midnight. Nothing leaves the Mac.
//

import Combine
import Foundation

@MainActor
final class UsageCounter: ObservableObject {
    @Published private(set) var questionsToday = 0
    @Published private(set) var jobsToday = 0
    private let defaults: UserDefaults
    private let calendar: Calendar
    private static let key = "usageCounterDay"

    init(defaults: UserDefaults = .standard, calendar: Calendar = .current) {
        self.defaults = defaults
        self.calendar = calendar
        load()
    }

    func countQuestion(now: Date = Date()) { bump(\.questionsToday, now: now); record("questions", now: now) }
    func countJob(now: Date = Date()) { bump(\.jobsToday, now: now); record("jobs", now: now) }
    /// Which brain answered (ChatGPT, Claude, Gemini).
    func countBrain(_ name: String, now: Date = Date()) { record("brain:" + name, now: now) }

    private func dayStamp(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
    }

    private func load(now: Date = Date()) {
        guard let stored = defaults.dictionary(forKey: Self.key), stored["day"] as? String == dayStamp(now) else {
            questionsToday = 0; jobsToday = 0; return
        }
        questionsToday = stored["questions"] as? Int ?? 0
        jobsToday = stored["jobs"] as? Int ?? 0
    }

    private func bump(_ counter: ReferenceWritableKeyPath<UsageCounter, Int>, now: Date) {
        load(now: now)
        self[keyPath: counter] += 1
        defaults.set(["day": dayStamp(now), "questions": questionsToday, "jobs": jobsToday], forKey: Self.key)
    }

    // MARK: History (last 60 days, on this Mac)

    private static let historyKey = "usageHistory"

    private func record(_ counter: String, now: Date) {
        var history = defaults.dictionary(forKey: Self.historyKey) as? [String: [String: Int]] ?? [:]
        let day = dayStamp(now)
        history[day, default: [:]][counter, default: 0] += 1
        // Keep 60 days.
        if history.count > 60, let cutoff = calendar.date(byAdding: .day, value: -60, to: now) {
            let keep = Set((0...60).compactMap { calendar.date(byAdding: .day, value: -$0, to: now) }.map(dayStamp))
            history = history.filter { keep.contains($0.key) }
            _ = cutoff
        }
        defaults.set(history, forKey: Self.historyKey)
        objectWillChange.send()
    }

    /// Questions per day for the last `days` days, oldest first.
    func dailyQuestions(days: Int = 14, now: Date = Date()) -> [(day: Date, count: Int)] {
        let history = defaults.dictionary(forKey: Self.historyKey) as? [String: [String: Int]] ?? [:]
        return (0..<days).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: now) else { return nil }
            return (calendar.startOfDay(for: day), history[dayStamp(day)]?["questions"] ?? 0)
        }
    }

    /// This calendar month's totals.
    func monthTotals(now: Date = Date()) -> (questions: Int, jobs: Int, brains: [String: Int]) {
        let history = defaults.dictionary(forKey: Self.historyKey) as? [String: [String: Int]] ?? [:]
        let month = calendar.dateComponents([.year, .month], from: now)
        var questions = 0, jobs = 0
        var brains: [String: Int] = [:]
        for (day, counters) in history {
            let parts = day.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3, parts[0] == month.year, parts[1] == month.month else { continue }
            questions += counters["questions"] ?? 0
            jobs += counters["jobs"] ?? 0
            for (key, value) in counters where key.hasPrefix("brain:") { brains[String(key.dropFirst(6)), default: 0] += value }
        }
        return (questions, jobs, brains)
    }
}
