//
//  RoutineSchedule.swift
//  Luno
//
//  Schedules for routines. Stored as five-field cron ("0 9 * * *" =
//  every day at 9:00) in the routine's time zone; `RoutineRequest` turns
//  spoken phrases like "every morning at 9" or "every weekday at 6:30 pm"
//  into that form.
//

import Foundation

nonisolated struct CronSchedule: Equatable, Sendable {
    let expression: String
    let minutes: [Int]
    let hours: [Int]
    let daysOfMonth: Set<Int>
    let months: Set<Int>
    /// 0 = Sunday … 6 = Saturday.
    let daysOfWeek: Set<Int>
    let restrictsDayOfMonth: Bool
    let restrictsDayOfWeek: Bool

    init?(_ expression: String) {
        let fields = expression.split(whereSeparator: \.isWhitespace).map(String.init)
        guard fields.count == 5,
              let minutes = Self.values(fields[0], range: 0...59),
              let hours = Self.values(fields[1], range: 0...23),
              let daysOfMonth = Self.values(fields[2], range: 1...31),
              let months = Self.values(fields[3], range: 1...12),
              let daysOfWeek = Self.values(fields[4], range: 0...7) else { return nil }
        self.expression = fields.joined(separator: " ")
        self.minutes = minutes.sorted()
        self.hours = hours.sorted()
        self.daysOfMonth = Set(daysOfMonth)
        self.months = Set(months)
        self.daysOfWeek = Set(daysOfWeek.map { $0 == 7 ? 0 : $0 })
        restrictsDayOfMonth = fields[2] != "*"
        restrictsDayOfWeek = fields[4] != "*"
    }

    /// "*", "5", "1-5", "*/15", "0-30/10", and comma lists of those.
    private static func values(_ field: String, range: ClosedRange<Int>) -> [Int]? {
        var result = Set<Int>()
        for part in field.split(separator: ",", omittingEmptySubsequences: false) {
            let pieces = part.split(separator: "/", omittingEmptySubsequences: false)
            guard pieces.count <= 2 else { return nil }
            let step = pieces.count == 2 ? Int(pieces[1]) : 1
            guard let step, step > 0 else { return nil }
            var low = range.lowerBound, high = range.upperBound
            if pieces[0] != "*" {
                let bounds = pieces[0].split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
                guard (1...2).contains(bounds.count), bounds.allSatisfy({ $0 != nil }) else { return nil }
                low = bounds[0]!
                high = bounds.count == 2 ? bounds[1]! : (pieces.count == 2 ? range.upperBound : low)
            }
            guard range.contains(low), range.contains(high), low <= high else { return nil }
            result.formUnion(stride(from: low, through: high, by: step))
        }
        return result.isEmpty ? nil : Array(result)
    }

    /// Standard cron: if both day fields are restricted, either may match.
    private func dayMatches(_ components: DateComponents) -> Bool {
        guard let day = components.day, let month = components.month, let weekday = components.weekday,
              months.contains(month) else { return false }
        let dayOfMonthMatch = daysOfMonth.contains(day)
        let dayOfWeekMatch = daysOfWeek.contains(weekday - 1)
        switch (restrictsDayOfMonth, restrictsDayOfWeek) {
        case (true, true): return dayOfMonthMatch || dayOfWeekMatch
        case (true, false): return dayOfMonthMatch
        case (false, true): return dayOfWeekMatch
        case (false, false): return true
        }
    }

    private func calendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    /// The first run strictly after `date`.
    func nextFire(after date: Date, in timeZone: TimeZone) -> Date? {
        let calendar = calendar(timeZone)
        var day = calendar.startOfDay(for: date)
        for _ in 0..<(366 * 5) {
            let components = calendar.dateComponents([.year, .month, .day, .weekday], from: day)
            if dayMatches(components) {
                for hour in hours {
                    for minute in minutes {
                        var candidate = components
                        candidate.hour = hour
                        candidate.minute = minute
                        candidate.weekday = nil
                        if let fire = calendar.date(from: candidate), fire > date { return fire }
                    }
                }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
            day = next
        }
        return nil
    }

    /// The latest run at or before `date`.
    func previousFire(atOrBefore date: Date, in timeZone: TimeZone) -> Date? {
        let calendar = calendar(timeZone)
        var day = calendar.startOfDay(for: date)
        for _ in 0..<(366 * 5) {
            let components = calendar.dateComponents([.year, .month, .day, .weekday], from: day)
            if dayMatches(components) {
                for hour in hours.reversed() {
                    for minute in minutes.reversed() {
                        var candidate = components
                        candidate.hour = hour
                        candidate.minute = minute
                        candidate.weekday = nil
                        if let fire = calendar.date(from: candidate), fire <= date { return fire }
                    }
                }
            }
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { return nil }
            day = previous
        }
        return nil
    }

    /// "Every day at 9:00", "Weekdays at 18:30", "Mondays at 10:00", "Every hour".
    var summary: String {
        func time(_ hour: Int, _ minute: Int) -> String {
            var components = DateComponents()
            components.hour = hour
            components.minute = minute
            let date = Calendar(identifier: .gregorian).date(from: components) ?? Date()
            return date.formatted(date: .omitted, time: .shortened)
        }
        let everyDayOfMonth = !restrictsDayOfMonth && months.count == 12
        if minutes.count == 1, hours.count == 24, everyDayOfMonth, !restrictsDayOfWeek {
            return minutes[0] == 0 ? "Every hour" : "Every hour at :\(String(format: "%02d", minutes[0]))"
        }
        guard minutes.count == 1, hours.count == 1, everyDayOfMonth else { return "Cron \(expression)" }
        let at = time(hours[0], minutes[0])
        if !restrictsDayOfWeek { return "Every day at \(at)" }
        if daysOfWeek == [1, 2, 3, 4, 5] { return "Weekdays at \(at)" }
        if daysOfWeek == [0, 6] { return "Weekends at \(at)" }
        let names = Calendar(identifier: .gregorian).weekdaySymbols
        return daysOfWeek.sorted().map { names[$0] + "s" }.joined(separator: ", ") + " at \(at)"
    }
}

/// Spoken schedules → cron. "every morning at 9 summarise my unread Gmail"
/// → ("0 9 * * *", "summarise my unread Gmail").
nonisolated enum RoutineRequest {
    struct Parsed: Equatable {
        let cron: String
        let task: String
    }

    static func parse(_ text: String) -> Parsed? {
        let lowered = text.lowercased()
        let time = #"(?:at\s+)?(noon|midnight|\d{1,2}(?::\d{2})?(?:\s*[ap]\.?m\.?)?)"#
        let days = "monday|tuesday|wednesday|thursday|friday|saturday|sunday"
        let patterns: [(String, (_ groups: [String]) -> String?)] = [
            (#"\b(?:cron\s+)?((?:[\d*,/-]+\s+){4}[\d*,/-]+)\b"#, { groups in CronSchedule(groups[1]).map(\.expression) }),
            (#"\bevery\s+(\d+)\s+minutes?\b"#, { groups in Int(groups[1]).flatMap { (5...59).contains($0) ? "*/\($0) * * * *" : nil } }),
            (#"\bevery\s+(\d+)\s+hours?\b"#, { groups in Int(groups[1]).flatMap { (1...23).contains($0) ? "0 */\($0) * * *" : nil } }),
            (#"\bevery\s+hour\b"#, { _ in "0 * * * *" }),
            (#"\bevery\s+(weekday|weekend)s?\s+"# + time, { groups in
                clock(groups[2], context: nil).map { "\($0.minute) \($0.hour) * * \(groups[1] == "weekday" ? "1-5" : "0,6")" } }),
            (#"\bevery\s+("# + days + #")s?\s+(?:(morning|afternoon|evening|night)\s+)?"# + time, { groups in
                clock(groups[3], context: groups[2]).map { "\($0.minute) \($0.hour) * * \(weekdayNumber(groups[1]))" } }),
            (#"\bevery\s+week\s+on\s+("# + days + #")s?\s+"# + time, { groups in
                clock(groups[2], context: nil).map { "\($0.minute) \($0.hour) * * \(weekdayNumber(groups[1]))" } }),
            (#"\bevery\s+(day|morning|afternoon|evening|night)\s+"# + time, { groups in
                clock(groups[2], context: groups[1]).map { "\($0.minute) \($0.hour) * * *" } }),
            (#"\b(?:daily|every\s+day)\s+"# + time, { groups in clock(groups[1], context: nil).map { "\($0.minute) \($0.hour) * * *" } }),
            (#"\bevery\s+(morning|evening)\b"#, { groups in groups[1] == "morning" ? "0 8 * * *" : "0 18 * * *" }),
            (#"\bevery\s+week\b"#, { _ in "0 9 * * 1" }),
            (#"\bevery\s+month\s+on\s+the\s+(\d{1,2})(?:st|nd|rd|th)?\s+"# + time, { groups in
                guard let day = Int(groups[1]), (1...28).contains(day) else { return nil }
                return clock(groups[2], context: nil).map { "\($0.minute) \($0.hour) \(day) * *" } }),
        ]
        for (pattern, build) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: lowered, range: NSRange(lowered.startIndex..., in: lowered)) else { continue }
            let groups = (0..<match.numberOfRanges).map { index -> String in
                guard let range = Range(match.range(at: index), in: lowered) else { return "" }
                return String(lowered[range]).trimmingCharacters(in: .whitespaces)
            }
            guard let cron = build(groups), let matched = Range(match.range, in: text) else { continue }
            var task = text
            task.removeSubrange(matched)
            task = task.trimmingCharacters(in: CharacterSet(charactersIn: " ,.:;-–—").union(.whitespacesAndNewlines))
            for connector in ["to ", "and ", "please "] where task.lowercased().hasPrefix(connector) {
                task = String(task.dropFirst(connector.count))
            }
            guard task.count >= 3 else { return nil }
            return Parsed(cron: cron, task: task)
        }
        return nil
    }

    private static func weekdayNumber(_ name: String) -> Int {
        ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"].firstIndex(of: name) ?? 1
    }

    /// "9", "9am", "9:30 pm", "21:00", "noon", "midnight". A bare hour reads
    /// as morning, or as afternoon/evening when the phrase says so.
    static func clock(_ text: String, context: String?) -> (hour: Int, minute: Int)? {
        let text = text.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: " ", with: "")
        if text == "noon" { return (12, 0) }
        if text == "midnight" { return (0, 0) }
        let isPM = text.hasSuffix("pm"), isAM = text.hasSuffix("am")
        let digits = (isPM || isAM) ? String(text.dropLast(2)) : text
        let parts = digits.split(separator: ":")
        guard let hourValue = parts.first.flatMap({ Int($0) }) else { return nil }
        let minute = parts.count > 1 ? Int(parts[1]) ?? -1 : 0
        var hour = hourValue
        if isPM, hour < 12 { hour += 12 }
        if isAM, hour == 12 { hour = 0 }
        if !isPM, !isAM, hour < 12, ["afternoon", "evening", "night"].contains(context ?? "") { hour += 12 }
        guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return (hour, minute)
    }
}
