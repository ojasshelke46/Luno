//
//  Routines.swift
//  Luno
//
//  Routines are agent jobs on a schedule ("every morning at 9 summarise my
//  unread Gmail"). They're stored in Supabase through the Worker's
//  /routines routes and cached on the Mac, so the scheduler works offline;
//  without an account they live on this Mac only. The scheduler runs inside
//  the app: a 30-second tick plus a check on wake and launch. A run that was
//  missed while the Mac slept or Luno was closed runs once when it's back.
//

import AppKit
import Combine
import os

struct Routine: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var instructions: String
    var scheduleCron: String
    var timezone: String
    var enabled: Bool
    var lastRunAt: Date?
    var nextRunAt: Date?
    var createdAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, title, instructions, timezone, enabled
        case scheduleCron = "schedule_cron"
        case lastRunAt = "last_run_at"
        case nextRunAt = "next_run_at"
        case createdAt = "created_at"
    }

    /// Created while signed out or offline; pushed to Supabase later.
    var isLocalOnly: Bool { id.hasPrefix("local-") }
    var schedule: CronSchedule? { CronSchedule(scheduleCron) }
    var timeZone: TimeZone { TimeZone(identifier: timezone) ?? .current }

    func nextRun(after date: Date) -> Date? { schedule?.nextFire(after: date, in: timeZone) }

    /// The scheduled time this routine owes a run for, if any: the latest
    /// scheduled time not yet covered by a run (several missed runs → one).
    func dueRun(at now: Date) -> Date? {
        guard enabled, let due = schedule?.previousFire(atOrBefore: now, in: timeZone) else { return nil }
        let covered = lastRunAt ?? createdAt ?? .distantPast
        return due > covered ? due : nil
    }
}

/// Where routines are stored beyond the Mac.
@MainActor
protocol RoutineRemote: AnyObject {
    var isAvailable: Bool { get }
    func list() async throws -> [Routine]
    func create(_ routine: Routine) async throws -> Routine
    func update(_ routine: Routine) async throws -> Routine
    func delete(id: String) async throws
}

/// The Worker's /routines routes (Supabase, row level security per user).
@MainActor
final class WorkerRoutineRemote: RoutineRemote {
    private let backendClient: BackendClient
    private let isSignedIn: () -> Bool

    init(backendClient: BackendClient, isSignedIn: @escaping () -> Bool) {
        self.backendClient = backendClient
        self.isSignedIn = isSignedIn
    }

    var isAvailable: Bool { backendClient.isConfigured && isSignedIn() }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = fractional.date(from: text) ?? ISO8601DateFormatter().date(from: text) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad date \(text)"))
        }
        return decoder
    }()

    private static func body(_ routine: Routine) throws -> Data {
        var fields: [String: Any] = ["title": routine.title, "instructions": routine.instructions, "schedule_cron": routine.scheduleCron,
                                     "timezone": routine.timezone, "enabled": routine.enabled]
        let formatter = ISO8601DateFormatter()
        fields["last_run_at"] = routine.lastRunAt.map(formatter.string) ?? NSNull()
        fields["next_run_at"] = routine.nextRunAt.map(formatter.string) ?? NSNull()
        return try JSONSerialization.data(withJSONObject: fields)
    }

    func list() async throws -> [Routine] {
        struct Listing: Decodable { let routines: [Routine] }
        let (data, _) = try await backendClient.sendAuthorized(path: "/routines", method: "GET")
        return try Self.decoder.decode(Listing.self, from: data).routines
    }

    func create(_ routine: Routine) async throws -> Routine {
        struct Created: Decodable { let routine: Routine }
        let (data, _) = try await backendClient.sendAuthorized(path: "/routines", method: "POST", jsonBody: try Self.body(routine))
        return try Self.decoder.decode(Created.self, from: data).routine
    }

    func update(_ routine: Routine) async throws -> Routine {
        struct Updated: Decodable { let routine: Routine }
        let (data, _) = try await backendClient.sendAuthorized(path: "/routines/\(routine.id)", method: "PATCH", jsonBody: try Self.body(routine))
        return try Self.decoder.decode(Updated.self, from: data).routine
    }

    func delete(id: String) async throws {
        _ = try await backendClient.sendAuthorized(path: "/routines/\(id)", method: "DELETE")
    }
}

@MainActor
final class RoutineStore: ObservableObject {
    @Published private(set) var routines: [Routine] = []
    @Published private(set) var syncStatus = ""

    private let cacheURL: URL
    private let remote: RoutineRemote?
    private static let logger = Logger(subsystem: "in.luno.app", category: "routines")

    static var defaultCacheURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Luno/routines.json")
    }

    init(cacheURL: URL = RoutineStore.defaultCacheURL, remote: RoutineRemote?) {
        self.cacheURL = cacheURL
        self.remote = remote
        if let data = try? Data(contentsOf: cacheURL), let cached = try? Self.decoder.decode([Routine].self, from: data) {
            routines = cached
        }
        updateStatus(nil)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    private func saveCache() {
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Self.encoder.encode(routines).write(to: cacheURL, options: .atomic)
    }

    private func updateStatus(_ error: Error?) {
        if let error {
            syncStatus = "Couldn't sync: \(error.localizedDescription) Changes are kept on this Mac."
        } else if remote?.isAvailable == true {
            syncStatus = "Synced with your Luno account"
        } else {
            syncStatus = "Saved on this Mac. Sign in to keep them in your account."
        }
    }

    /// Pulls the account's routines, pushing any made while offline first.
    func refresh() async {
        guard let remote, remote.isAvailable else { updateStatus(nil); return }
        do {
            for local in routines where local.isLocalOnly {
                let created = try await remote.create(local)
                replace(local.id, with: created)
            }
            let remoteRoutines = try await remote.list()
            // Keep the later last run if a run happened while offline.
            routines = remoteRoutines.map { incoming in
                var merged = incoming
                if let local = routines.first(where: { $0.id == incoming.id }), let localRun = local.lastRunAt,
                   localRun > (incoming.lastRunAt ?? .distantPast) {
                    merged.lastRunAt = localRun
                }
                return merged
            }
            saveCache()
            updateStatus(nil)
        } catch {
            Self.logger.error("routine sync failed: \(error.localizedDescription, privacy: .public)")
            updateStatus(error)
        }
    }

    @discardableResult
    func create(title: String, instructions: String, cron: String, timezone: String = TimeZone.current.identifier) async -> Routine? {
        guard CronSchedule(cron) != nil else { return nil }
        let now = Date()
        var routine = Routine(id: "local-\(UUID().uuidString)", title: title, instructions: instructions, scheduleCron: cron,
                              timezone: timezone, enabled: true, lastRunAt: nil, nextRunAt: nil, createdAt: now)
        routine.nextRunAt = routine.nextRun(after: now)
        routines.append(routine)
        saveCache()
        let localID = routine.id
        await push(routine) { remote, routine in try await remote.create(routine) }
        // The account copy replaces the local one under a new id.
        return routines.first { $0.id == localID } ?? routines.last { $0.title == title }
    }

    func update(_ routine: Routine) async {
        guard let index = routines.firstIndex(where: { $0.id == routine.id }) else { return }
        var routine = routine
        routine.nextRunAt = routine.enabled ? routine.nextRun(after: Date()) : nil
        routines[index] = routine
        saveCache()
        await push(routine) { remote, routine in routine.isLocalOnly ? try await remote.create(routine) : try await remote.update(routine) }
    }

    func setEnabled(_ id: String, _ enabled: Bool) async {
        guard var routine = routines.first(where: { $0.id == id }) else { return }
        routine.enabled = enabled
        // Resuming doesn't replay the runs skipped while paused.
        if enabled { routine.lastRunAt = max(routine.lastRunAt ?? .distantPast, Date()) }
        await update(routine)
    }

    func markRun(_ id: String, at date: Date) async {
        guard var routine = routines.first(where: { $0.id == id }) else { return }
        routine.lastRunAt = date
        await update(routine)
    }

    func delete(_ id: String) async {
        let removed = routines.first { $0.id == id }
        routines.removeAll { $0.id == id }
        saveCache()
        guard let removed, !removed.isLocalOnly, let remote, remote.isAvailable else { return }
        do { try await remote.delete(id: id); updateStatus(nil) } catch { updateStatus(error) }
    }

    private func push(_ routine: Routine, _ send: @MainActor (RoutineRemote, Routine) async throws -> Routine) async {
        guard let remote, remote.isAvailable else { updateStatus(nil); return }
        do {
            let stored = try await send(remote, routine)
            replace(routine.id, with: stored)
            saveCache()
            updateStatus(nil)
        } catch {
            Self.logger.error("routine save failed: \(error.localizedDescription, privacy: .public)")
            updateStatus(error)
        }
    }

    private func replace(_ id: String, with routine: Routine) {
        if let index = routines.firstIndex(where: { $0.id == id }) { routines[index] = routine }
    }
}

/// Runs routines on time while Luno is open, and once for any run missed
/// while the Mac slept or Luno was closed.
@MainActor
final class RoutineScheduler {
    private let store: RoutineStore
    private let run: (Routine) -> Void
    private let now: () -> Date
    private var timer: Timer?
    private var wakeObserver: NSObjectProtocol?
    /// Scheduled times already started this session, so a slow sync can't double-run.
    private var started: Set<String> = []
    private static let logger = Logger(subsystem: "in.luno.app", category: "routines")

    init(store: RoutineStore, now: @escaping () -> Date = Date.init, run: @escaping (Routine) -> Void) {
        self.store = store
        self.now = now
        self.run = run
    }

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.checkDue() }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                // Give Wi-Fi a moment, then sync and catch up.
                guard let self else { return }
                Task { await self.catchUpAfterWake() }
            }
        }
        Task { await store.refresh(); checkDue() }
    }

    private func catchUpAfterWake() async {
        try? await Task.sleep(for: .seconds(8))
        await store.refresh()
        checkDue()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
    }

    /// Starts every routine that owes a run. Returns the ones started.
    @discardableResult
    func checkDue() -> [Routine] {
        let current = now()
        var startedNow: [Routine] = []
        for routine in store.routines {
            guard let due = routine.dueRun(at: current) else { continue }
            let key = "\(routine.id)@\(Int(due.timeIntervalSince1970))"
            guard !started.contains(key) else { continue }
            started.insert(key)
            let missedBy = current.timeIntervalSince(due)
            Self.logger.info("⏰ routine \(routine.title, privacy: .public) due \(due, privacy: .public)\(missedBy > 120 ? " (missed, catching up)" : "", privacy: .public)")
            startedNow.append(routine)
            run(routine)
            Task { await store.markRun(routine.id, at: current) }
        }
        return startedNow
    }
}
