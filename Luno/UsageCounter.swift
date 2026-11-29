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

    func countQuestion(now: Date = Date()) { bump(\.questionsToday, now: now) }
    func countJob(now: Date = Date()) { bump(\.jobsToday, now: now) }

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
}
