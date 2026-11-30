//
//  LunoLog.swift
//  Luno
//
//  Verbose diagnostic logging, one category per concern, under subsystem
//  in.luno.app: router decisions, the lane and provider used, the tools sent
//  to the model, Codex app-server JSON-RPC traffic, the browser extension's
//  connection and the computer controller's state. On by default in Debug
//  builds (Settings key "LunoVerboseLogging"). Structure (methods, lanes,
//  decisions) is public; user content is private, so Console redacts it
//  unless the Mac has opted in to private data.
//
//    log stream --level debug --predicate 'subsystem == "in.luno.app"'
//

import Foundation
import os

nonisolated enum LunoLog {
    static let subsystem = "in.luno.app"
    static let router = Logger(subsystem: subsystem, category: "router")
    static let lane = Logger(subsystem: subsystem, category: "lane")
    static let tools = Logger(subsystem: subsystem, category: "tools")
    static let codex = Logger(subsystem: subsystem, category: "codex-rpc")
    static let browser = Logger(subsystem: subsystem, category: "browser")
    static let controller = Logger(subsystem: subsystem, category: "controller")
    static let tasks = Logger(subsystem: subsystem, category: "tasks")

    static var isVerbose: Bool {
        #if DEBUG
        UserDefaults.standard.object(forKey: "LunoVerboseLogging") as? Bool ?? true
        #else
        UserDefaults.standard.bool(forKey: "LunoVerboseLogging")
        #endif
    }

    /// "router" · "voice → system command (brightness)". Also printed to the
    /// Xcode console in Debug so a reproduction shows up next to the app's output.
    static func note(_ logger: Logger, _ category: String, _ message: String, detail: String? = nil) {
        guard isVerbose else { return }
        if let detail {
            logger.debug("\(message, privacy: .public) · \(detail, privacy: .private)")
        } else {
            logger.debug("\(message, privacy: .public)")
        }
        #if DEBUG
        print("🔎 [\(category)] \(message)\(detail.map { " · \(String($0.prefix(160)))" } ?? "")")
        #endif
    }

    /// A JSON-RPC frame without its payload: direction, method, id and size.
    static func rpc(_ direction: String, _ frame: [String: Any], bytes: Int) {
        guard isVerbose else { return }
        let method = frame["method"] as? String ?? (frame["error"] != nil ? "error" : "result")
        let id = frame["id"].map { "\($0)" } ?? "-"
        note(codex, "codex-rpc", "\(direction) \(method) id=\(id) \(bytes) B")
    }
}
