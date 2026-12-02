//
//  EvalAdapter.swift
//  How the eval reads Luno's decisions: which helper runs an intent and
//  which tools that helper is allowed (AgentToolPolicy, enforced in code).
//

enum EvalAdapter {
    static func agent(for intent: Intent, transcript: String) -> String {
        switch intent {
        case .job: SubagentKind.classify(task: AgentTrigger.task(in: transcript) ?? transcript).rawValue
        // Files are written by FileMaker: the Writer's tools.
        case .makeFile: SubagentKind.writer.rawValue
        // The browser engine (a background Chrome tab through the extension).
        case .browserTask: SubagentKind.browser.rawValue
        case .appTask, .message: SubagentKind.operator.rawValue
        default: "none"
        }
    }

    static func tools(for agent: String) -> Set<String> {
        SubagentKind(rawValue: agent).map(AgentToolPolicy.tools(for:)) ?? []
    }

    static func messageMode(_ slots: MessageSlots?) -> String { slots?.mode.rawValue ?? "none" }
    static func lunoWrites(_ slots: MessageSlots?) -> Bool { slots?.textSource == .lunoWrote }
}
